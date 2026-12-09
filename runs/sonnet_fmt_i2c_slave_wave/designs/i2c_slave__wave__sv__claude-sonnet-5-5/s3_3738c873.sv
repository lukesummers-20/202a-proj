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

    typedef enum logic [2:0] {S_IGN, S_ADDR, S_WPTR, S_WDATA, S_RDATA} state_t;

    state_t      state;
    logic [3:0]  cnt;
    logic [7:0]  shift;
    logic [7:0]  tx;
    logic [7:0]  ptr;
    logic        dir;

    // synchronizers and glitch filters
    logic sc1, sc2, sd1, sd2;
    logic scl_f, sda_f, scl_p, sda_p;
    logic [2:0] scl_c, sda_c;

    logic scl_rise, scl_fall, sda_rise, sda_fall, start_c, stop_c;
    logic [7:0] byte_w;
    logic [7:0] rd;

    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign sda_rise = sda_f & ~sda_p;
    assign sda_fall = ~sda_f & sda_p;
    assign start_c  = sda_fall & scl_f & scl_p;
    assign stop_c   = sda_rise & scl_f & scl_p;
    assign byte_w   = {shift[6:0], sda_f};

    always_comb begin
        case (ptr)
            8'd0:    rd = reg0_o;
            8'd1:    rd = reg1_o;
            8'd2:    rd = reg2_o;
            8'd3:    rd = reg3_o;
            8'd4:    rd = reg4_i;
            8'd5:    rd = reg5_i;
            8'd6:    rd = reg6_i;
            8'd7:    rd = reg7_i;
            default: rd = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            sc1 <= scl;  sc2 <= scl;  scl_f <= scl;  scl_p <= scl;  scl_c <= 3'd0;
            sd1 <= sda_i; sd2 <= sda_i; sda_f <= sda_i; sda_p <= sda_i; sda_c <= 3'd0;
            state  <= S_IGN;
            cnt    <= 4'd0;
            shift  <= 8'h00;
            tx     <= 8'h00;
            ptr    <= 8'h00;
            dir    <= 1'b0;
            sda_o  <= 1'b1;
            reg0_o <= 8'h00;
            reg1_o <= 8'h00;
            reg2_o <= 8'h00;
            reg3_o <= 8'h00;
        end else begin
            // synchronizers
            sc1 <= scl;   sc2 <= sc1;
            sd1 <= sda_i; sd2 <= sd1;

            // glitch filter: need 5 consecutive differing samples
            if (sc2 == scl_f) scl_c <= 3'd0;
            else if (scl_c == 3'd4) begin
                scl_f <= sc2;
                scl_c <= 3'd0;
            end else scl_c <= scl_c + 3'd1;

            if (sd2 == sda_f) sda_c <= 3'd0;
            else if (sda_c == 3'd4) begin
                sda_f <= sd2;
                sda_c <= 3'd0;
            end else sda_c <= sda_c + 3'd1;

            scl_p <= scl_f;
            sda_p <= sda_f;

            // protocol
            if (start_c) begin
                state <= S_ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= S_IGN;
                sda_o <= 1'b1;
            end else if (scl_rise) begin
                if (state != S_IGN) begin
                    if (cnt < 4'd8) begin
                        shift <= byte_w;
                        cnt   <= cnt + 4'd1;
                        if (cnt == 4'd7) begin
                            case (state)
                                S_ADDR: begin
                                    if (byte_w[7:1] == 7'h3C) dir <= byte_w[0];
                                    else state <= S_IGN;
                                end
                                S_WPTR: begin
                                    ptr   <= byte_w;
                                    state <= S_WDATA;
                                end
                                S_WDATA: begin
                                    case (ptr)
                                        8'd0: reg0_o <= byte_w;
                                        8'd1: reg1_o <= byte_w;
                                        8'd2: reg2_o <= byte_w;
                                        8'd3: reg3_o <= byte_w;
                                        default: ;
                                    endcase
                                    ptr <= ptr + 8'd1;
                                end
                                S_RDATA: begin
                                    ptr <= ptr + 8'd1;
                                end
                                default: ;
                            endcase
                        end
                    end else if (cnt == 4'd8) begin
                        cnt <= 4'd9;
                        if (state == S_RDATA && sda_f) state <= S_IGN;
                    end
                end
            end else if (scl_fall) begin
                if (state != S_IGN) begin
                    if (cnt == 4'd8) begin
                        if (state == S_RDATA) sda_o <= 1'b1;
                        else                  sda_o <= 1'b0;
                    end else if (cnt == 4'd9) begin
                        cnt <= 4'd0;
                        if ((state == S_ADDR && dir) || state == S_RDATA) begin
                            state <= S_RDATA;
                            tx    <= rd;
                            sda_o <= rd[7];
                        end else begin
                            if (state == S_ADDR) state <= S_WPTR;
                            sda_o <= 1'b1;
                        end
                    end else if (state == S_RDATA && cnt != 4'd0) begin
                        sda_o <= tx[~cnt[2:0]];
                    end
                end
            end
        end
    end

endmodule
