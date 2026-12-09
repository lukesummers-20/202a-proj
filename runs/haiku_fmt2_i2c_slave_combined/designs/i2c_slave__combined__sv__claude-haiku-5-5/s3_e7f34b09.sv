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

    typedef enum logic [2:0] {
        S_IDLE = 3'd0,
        S_ADDR = 3'd1,
        S_WR   = 3'd2,
        S_RD   = 3'd3,
        S_IGN  = 3'd4
    } state_t;

    state_t state;

    // Input synchronisation and glitch filter (signal must hold 5 clk cycles)
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic [4:0] scl_hist, sda_hist;
    logic scl_f, sda_f, scl_p, sda_p;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1   <= 1'b1;
            scl_s2   <= 1'b1;
            sda_s1   <= 1'b1;
            sda_s2   <= 1'b1;
            scl_hist <= 5'h1F;
            sda_hist <= 5'h1F;
            scl_f    <= 1'b1;
            sda_f    <= 1'b1;
            scl_p    <= 1'b1;
            sda_p    <= 1'b1;
        end else begin
            scl_s1   <= scl;
            scl_s2   <= scl_s1;
            sda_s1   <= sda_i;
            sda_s2   <= sda_s1;
            scl_hist <= {scl_hist[3:0], scl_s2};
            sda_hist <= {sda_hist[3:0], sda_s2};
            if (scl_hist == 5'h1F)      scl_f <= 1'b1;
            else if (scl_hist == 5'h00) scl_f <= 1'b0;
            if (sda_hist == 5'h1F)      sda_f <= 1'b1;
            else if (sda_hist == 5'h00) sda_f <= 1'b0;
            scl_p <= scl_f;
            sda_p <= sda_f;
        end
    end

    // Event detection
    logic rise_ev, fall_ev, start_ev, stop_ev;
    always_comb begin
        rise_ev  = scl_f & ~scl_p;
        fall_ev  = ~scl_f & scl_p;
        start_ev = sda_p & ~sda_f & scl_f;
        stop_ev  = ~sda_p & sda_f & scl_f;
    end

    // Protocol state
    logic [7:0] ptr;
    logic [7:0] rx;
    logic [7:0] tx;
    logic [3:0] cnt;
    logic       rw_r;
    logic       wfirst;
    logic       ackbit;

    logic [7:0] rx_full;
    logic [7:0] rd_byte;

    always_comb begin
        rx_full = {rx[6:0], sda_f};
    end

    // Register read mux (registers 8..255 read as 0)
    always_comb begin
        case (ptr)
            8'd0:    rd_byte = reg0_o;
            8'd1:    rd_byte = reg1_o;
            8'd2:    rd_byte = reg2_o;
            8'd3:    rd_byte = reg3_o;
            8'd4:    rd_byte = reg4_i;
            8'd5:    rd_byte = reg5_i;
            8'd6:    rd_byte = reg6_i;
            8'd7:    rd_byte = reg7_i;
            default: rd_byte = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            sda_o  <= 1'b1;
            ptr    <= 8'd0;
            rx     <= 8'd0;
            tx     <= 8'd0;
            cnt    <= 4'd0;
            rw_r   <= 1'b0;
            wfirst <= 1'b0;
            ackbit <= 1'b0;
            reg0_o <= 8'd0;
            reg1_o <= 8'd0;
            reg2_o <= 8'd0;
            reg3_o <= 8'd0;
        end else if (start_ev) begin
            state  <= S_ADDR;
            sda_o  <= 1'b1;
            cnt    <= 4'd0;
            wfirst <= 1'b0;
        end else if (stop_ev) begin
            state <= S_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                S_ADDR: begin
                    if (rise_ev) begin
                        cnt <= cnt + 4'd1;
                        if (cnt < 4'd8) rx <= rx_full;
                        if (cnt == 4'd7) begin
                            rw_r <= sda_f;
                            if (rx_full[7:1] != 7'h3C) state <= S_IGN;
                        end
                    end else if (fall_ev) begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b0;             // acknowledge address
                        end else if (cnt == 4'd9) begin
                            cnt <= 4'd0;
                            if (rw_r) begin
                                state <= S_RD;
                                tx    <= rd_byte;
                                ptr   <= ptr + 8'd1;
                                sda_o <= rd_byte[7];
                            end else begin
                                state  <= S_WR;
                                wfirst <= 1'b1;
                                sda_o  <= 1'b1;
                            end
                        end
                    end
                end

                S_WR: begin
                    if (rise_ev) begin
                        cnt <= cnt + 4'd1;
                        if (cnt < 4'd8) rx <= rx_full;
                        if (cnt == 4'd7) begin
                            wfirst <= 1'b0;
                            if (wfirst) begin
                                ptr <= rx_full;
                            end else begin
                                if (ptr[7:2] == 6'd0) begin
                                    case (ptr[1:0])
                                        2'd0: reg0_o <= rx_full;
                                        2'd1: reg1_o <= rx_full;
                                        2'd2: reg2_o <= rx_full;
                                        default: reg3_o <= rx_full;
                                    endcase
                                end
                                ptr <= ptr + 8'd1;
                            end
                        end
                    end else if (fall_ev) begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b0;             // acknowledge byte
                        end else if (cnt == 4'd9) begin
                            sda_o <= 1'b1;
                            cnt   <= 4'd0;
                        end
                    end
                end

                S_RD: begin
                    if (rise_ev) begin
                        cnt <= cnt + 4'd1;
                        if (cnt == 4'd8) ackbit <= sda_f;   // 1 = not acknowledged
                    end else if (fall_ev) begin
                        if (cnt >= 4'd1 && cnt <= 4'd7) begin
                            sda_o <= tx[3'd7 - cnt[2:0]];
                        end else if (cnt == 4'd8) begin
                            sda_o <= 1'b1;             // release for master ACK
                        end else if (cnt == 4'd9) begin
                            if (ackbit) begin
                                state <= S_IGN;
                                sda_o <= 1'b1;
                            end else begin
                                tx    <= rd_byte;
                                ptr   <= ptr + 8'd1;
                                sda_o <= rd_byte[7];
                                cnt   <= 4'd0;
                            end
                        end
                    end
                end

                S_IGN: begin
                    sda_o <= 1'b1;
                end

                default: begin
                    // S_IDLE: wait for START
                    sda_o <= 1'b1;
                end
            endcase
        end
    end

endmodule
