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

    // ---------------- synchronizer + glitch filter ----------------
    logic [1:0] scl_s, sda_s;
    logic       scl_f, sda_f, scl_d, sda_d;
    logic [2:0] scl_c, sda_c;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s <= 2'b11;
            sda_s <= 2'b11;
            scl_f <= 1'b1;
            sda_f <= 1'b1;
            scl_d <= 1'b1;
            sda_d <= 1'b1;
            scl_c <= 3'd0;
            sda_c <= 3'd0;
        end else begin
            scl_s <= {scl_s[0], scl};
            sda_s <= {sda_s[0], sda_i};
            scl_d <= scl_f;
            sda_d <= sda_f;

            if (scl_s[1] == scl_f) scl_c <= 3'd0;
            else if (scl_c == 3'd5) begin
                scl_f <= scl_s[1];
                scl_c <= 3'd0;
            end else scl_c <= scl_c + 3'd1;

            if (sda_s[1] == sda_f) sda_c <= 3'd0;
            else if (sda_c == 3'd5) begin
                sda_f <= sda_s[1];
                sda_c <= 3'd0;
            end else sda_c <= sda_c + 3'd1;
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = scl_f & ~scl_d;
    assign scl_fall = ~scl_f & scl_d;
    assign start_c  = ~sda_f & sda_d & scl_f;
    assign stop_c   = sda_f & ~sda_d & scl_f;

    // ---------------- main FSM ----------------
    typedef enum logic [2:0] {
        S_IDLE,
        S_ADDR,
        S_ADDR_ACK,
        S_WRX,
        S_WACK,
        S_RDATA,
        S_RACK
    } state_t;

    state_t state;
    logic [3:0] cnt;
    logic [7:0] sh;
    logic [7:0] tx;
    logic [7:0] ptr;
    logic       rw;
    logic       first;   // next written byte is the pointer byte
    logic       ackbit;
    logic [7:0] regs0, regs1, regs2, regs3;

    assign reg0_o = regs0;
    assign reg1_o = regs1;
    assign reg2_o = regs2;
    assign reg3_o = regs3;

    logic [7:0] rd_data;
    always_comb begin
        case (ptr)
            8'd0:    rd_data = regs0;
            8'd1:    rd_data = regs1;
            8'd2:    rd_data = regs2;
            8'd3:    rd_data = regs3;
            8'd4:    rd_data = reg4_i;
            8'd5:    rd_data = reg5_i;
            8'd6:    rd_data = reg6_i;
            8'd7:    rd_data = reg7_i;
            default: rd_data = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state  <= S_IDLE;
            cnt    <= 4'd0;
            sh     <= 8'd0;
            tx     <= 8'd0;
            ptr    <= 8'd0;
            rw     <= 1'b0;
            first  <= 1'b0;
            ackbit <= 1'b1;
            sda_o  <= 1'b1;
            regs0  <= 8'd0;
            regs1  <= 8'd0;
            regs2  <= 8'd0;
            regs3  <= 8'd0;
        end else begin
            if (start_c) begin
                state <= S_ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= S_IDLE;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    S_IDLE: begin
                        sda_o <= 1'b1;
                    end

                    S_ADDR, S_WRX: begin
                        if (scl_rise) begin
                            sh  <= {sh[6:0], sda_f};
                            cnt <= cnt + 4'd1;
                        end else if (scl_fall && cnt == 4'd8) begin
                            cnt <= 4'd0;
                            if (state == S_ADDR) begin
                                if (sh[7:1] == 7'h3C) begin
                                    rw    <= sh[0];
                                    first <= 1'b1;
                                    sda_o <= 1'b0;
                                    state <= S_ADDR_ACK;
                                end else begin
                                    sda_o <= 1'b1;
                                    state <= S_IDLE;
                                end
                            end else begin
                                sda_o <= 1'b0;
                                state <= S_WACK;
                                if (first) begin
                                    ptr   <= sh;
                                    first <= 1'b0;
                                end else begin
                                    ptr <= ptr + 8'd1;
                                    case (ptr)
                                        8'd0:    regs0 <= sh;
                                        8'd1:    regs1 <= sh;
                                        8'd2:    regs2 <= sh;
                                        8'd3:    regs3 <= sh;
                                        default: ;
                                    endcase
                                end
                            end
                        end
                    end

                    S_ADDR_ACK: begin
                        if (scl_fall) begin
                            cnt <= 4'd0;
                            if (!rw) begin
                                sda_o <= 1'b1;
                                state <= S_WRX;
                            end else begin
                                tx    <= rd_data;
                                sda_o <= rd_data[7];
                                ptr   <= ptr + 8'd1;
                                state <= S_RDATA;
                            end
                        end
                    end

                    S_WACK: begin
                        if (scl_fall) begin
                            sda_o <= 1'b1;
                            state <= S_WRX;
                            cnt   <= 4'd0;
                        end
                    end

                    S_RDATA: begin
                        if (scl_fall) begin
                            if (cnt == 4'd7) begin
                                sda_o <= 1'b1;
                                state <= S_RACK;
                                cnt   <= 4'd0;
                            end else begin
                                tx    <= {tx[6:0], 1'b0};
                                sda_o <= tx[6];
                                cnt   <= cnt + 4'd1;
                            end
                        end
                    end

                    S_RACK: begin
                        if (scl_rise) begin
                            ackbit <= sda_f;
                        end else if (scl_fall) begin
                            cnt <= 4'd0;
                            if (!ackbit) begin
                                tx    <= rd_data;
                                sda_o <= rd_data[7];
                                ptr   <= ptr + 8'd1;
                                state <= S_RDATA;
                            end else begin
                                sda_o <= 1'b1;
                                state <= S_IDLE;
                            end
                        end
                    end

                    default: begin
                        state <= S_IDLE;
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
