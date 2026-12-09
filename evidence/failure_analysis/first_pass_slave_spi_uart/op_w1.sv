module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);

    localparam logic [6:0] DEV_ADDR = 7'h3C;
    localparam int         FILT_N   = 6;   // consecutive samples required

    typedef enum logic [2:0] {
        S_IDLE,
        S_ADDR,
        S_WPTR,
        S_WDATA,
        S_READ
    } state_t;

    typedef struct packed {
        logic [1:0] sync;
        logic [2:0] cnt;
        logic       filt;
        logic       prev;
    } filt_t;

    filt_t fs, fd;   // scl, sda filters

    // ---------------- synchronizer + glitch filter ----------------
    always_ff @(posedge clk) begin
        if (rst) begin
            fs <= '{sync: 2'b11, cnt: 3'd0, filt: 1'b1, prev: 1'b1};
            fd <= '{sync: 2'b11, cnt: 3'd0, filt: 1'b1, prev: 1'b1};
        end else begin
            fs.sync <= {fs.sync[0], scl};
            fd.sync <= {fd.sync[0], sda_i};
            fs.prev <= fs.filt;
            fd.prev <= fd.filt;
            if (fs.sync[1] != fs.filt) begin
                if (fs.cnt == FILT_N - 1) begin
                    fs.filt <= fs.sync[1];
                    fs.cnt  <= 3'd0;
                end else
                    fs.cnt <= fs.cnt + 3'd1;
            end else
                fs.cnt <= 3'd0;
            if (fd.sync[1] != fd.filt) begin
                if (fd.cnt == FILT_N - 1) begin
                    fd.filt <= fd.sync[1];
                    fd.cnt  <= 3'd0;
                end else
                    fd.cnt <= fd.cnt + 3'd1;
            end else
                fd.cnt <= 3'd0;
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    always_comb begin
        scl_rise = fs.filt & ~fs.prev;
        scl_fall = ~fs.filt & fs.prev;
        start_c  = fs.filt & fs.prev & fd.prev & ~fd.filt;
        stop_c   = fs.filt & fs.prev & ~fd.prev & fd.filt;
    end

    // ---------------- protocol ----------------
    state_t     state;
    logic [3:0] bit_cnt;
    logic [7:0] rx;
    logic [7:0] tx;
    logic [7:0] ptr;
    logic       rw;
    logic       mack;

    logic [7:0] rd_data;
    always_comb begin
        case (ptr)
            8'd0:    rd_data = reg0_o;
            8'd1:    rd_data = reg1_o;
            8'd2:    rd_data = reg2_o;
            8'd3:    rd_data = reg3_o;
            8'd4:    rd_data = reg4_i;
            8'd5:    rd_data = reg5_i;
            8'd6:    rd_data = reg6_i;
            8'd7:    rd_data = reg7_i;
            default: rd_data = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= S_IDLE;
            bit_cnt <= 4'd0;
            rx      <= 8'h00;
            tx      <= 8'hFF;
            sda_o   <= 1'b1;
            rw      <= 1'b0;
            mack    <= 1'b0;
            ptr     <= 8'h00;
            reg0_o  <= 8'h00;
            reg1_o  <= 8'h00;
            reg2_o  <= 8'h00;
            reg3_o  <= 8'h00;
        end else if (start_c) begin
            state   <= S_ADDR;
            bit_cnt <= 4'd0;
            rx      <= 8'h00;
            sda_o   <= 1'b1;
        end else if (stop_c) begin
            state   <= S_IDLE;
            bit_cnt <= 4'd0;
            sda_o   <= 1'b1;
        end else if (state != S_IDLE) begin
            if (scl_rise) begin
                if (bit_cnt < 4'd8)
                    rx <= {rx[6:0], fd.filt};
                else
                    mack <= ~fd.filt;
            end else if (scl_fall && seen_rise) begin
                if (bit_cnt < 4'd7) begin
                    bit_cnt <= bit_cnt + 4'd1;
                    if (state == S_READ) begin
                        tx    <= {tx[6:0], 1'b1};
                        sda_o <= tx[6];
                    end
                end else if (bit_cnt == 4'd7) begin
                    bit_cnt <= 4'd8;
                    case (state)
                        S_ADDR: begin
                            if (rx[7:1] == DEV_ADDR) begin
                                rw    <= rx[0];
                                sda_o <= 1'b0;
                            end else begin
                                state <= S_IDLE;
                                sda_o <= 1'b1;
                            end
                        end
                        S_WPTR: begin
                            ptr   <= rx;
                            sda_o <= 1'b0;
                        end
                        S_WDATA: begin
                            case (ptr)
                                8'd0: reg0_o <= rx;
                                8'd1: reg1_o <= rx;
                                8'd2: reg2_o <= rx;
                                8'd3: reg3_o <= rx;
                                default: ;
                            endcase
                            ptr   <= ptr + 8'd1;
                            sda_o <= 1'b0;
                        end
                        S_READ: begin
                            ptr   <= ptr + 8'd1;
                            sda_o <= 1'b1;
                        end
                        default: sda_o <= 1'b1;
                    endcase
                end else begin
                    // end of acknowledge pulse
                    bit_cnt <= 4'd0;
                    case (state)
                        S_ADDR: begin
                            if (rw) begin
                                state <= S_READ;
                                tx    <= rd_data;
                                sda_o <= rd_data[7];
                            end else begin
                                state <= S_WPTR;
                                sda_o <= 1'b1;
                            end
                        end
                        S_WPTR, S_WDATA: begin
                            state <= S_WDATA;
                            sda_o <= 1'b1;
                        end
                        S_READ: begin
                            if (mack) begin
                                tx    <= rd_data;
                                sda_o <= rd_data[7];
                            end else begin
                                state <= S_IDLE;
                                sda_o <= 1'b1;
                            end
                        end
                        default: sda_o <= 1'b1;
                    endcase
                end
            end
        end else begin
            sda_o <= 1'b1;
        end
    end

logic seen_rise;
always_ff @(posedge clk) if (rst||start_c) seen_rise<=1'b0; else if (scl_rise) seen_rise<=1'b1;
endmodule
