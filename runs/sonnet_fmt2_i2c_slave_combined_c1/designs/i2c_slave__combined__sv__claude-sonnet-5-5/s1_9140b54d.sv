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
        S_IDLE  = 3'd0,
        S_ADDR  = 3'd1,
        S_PTR   = 3'd2,
        S_WDATA = 3'd3,
        S_RDATA = 3'd4
    } state_t;

    state_t state, nstate;

    // synchronizers and glitch filters
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f, scl_p, sda_p;
    logic [2:0] scl_c, sda_c;

    logic [3:0] cnt;
    logic [7:0] sh, txb, ptr;
    logic       ack_r;
    logic [7:0] rd_data;
    logic [7:0] rbyte;

    always_comb begin
        rbyte = {sh[6:0], sda_f};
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

    logic start_e, stop_e, rise_e, fall_e;
    always_comb begin
        start_e = scl_f & sda_p & ~sda_f;
        stop_e  = scl_f & ~sda_p & sda_f;
        rise_e  = scl_f & ~scl_p;
        fall_e  = ~scl_f & scl_p;
    end

    always_ff @(posedge clk) begin
        scl_s1 <= scl;
        scl_s2 <= scl_s1;
        sda_s1 <= sda_i;
        sda_s2 <= sda_s1;

        if (rst) begin
            scl_f  <= 1'b1;
            sda_f  <= 1'b1;
            scl_p  <= 1'b1;
            sda_p  <= 1'b1;
            scl_c  <= 3'd0;
            sda_c  <= 3'd0;
            state  <= S_IDLE;
            nstate <= S_IDLE;
            cnt    <= 4'd0;
            sh     <= 8'd0;
            txb    <= 8'd0;
            ptr    <= 8'd0;
            ack_r  <= 1'b0;
            sda_o  <= 1'b1;
            reg0_o <= 8'd0;
            reg1_o <= 8'd0;
            reg2_o <= 8'd0;
            reg3_o <= 8'd0;
        end else begin
            // glitch filters: need 5 consecutive differing samples
            scl_p <= scl_f;
            sda_p <= sda_f;
            if (scl_s2 != scl_f) begin
                if (scl_c == 3'd4) begin
                    scl_f <= scl_s2;
                    scl_c <= 3'd0;
                end else begin
                    scl_c <= scl_c + 3'd1;
                end
            end else begin
                scl_c <= 3'd0;
            end
            if (sda_s2 != sda_f) begin
                if (sda_c == 3'd4) begin
                    sda_f <= sda_s2;
                    sda_c <= 3'd0;
                end else begin
                    sda_c <= sda_c + 3'd1;
                end
            end else begin
                sda_c <= 3'd0;
            end

            if (start_e) begin
                state <= S_ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_e) begin
                state <= S_IDLE;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (rise_e) begin
                case (state)
                    S_ADDR, S_PTR, S_WDATA: begin
                        if (cnt < 4'd7) begin
                            sh  <= {sh[6:0], sda_f};
                            cnt <= cnt + 4'd1;
                        end else if (cnt == 4'd7) begin
                            cnt <= 4'd8;
                            if (state == S_ADDR) begin
                                if (rbyte[7:1] == 7'h3C) begin
                                    ack_r  <= 1'b1;
                                    nstate <= rbyte[0] ? S_RDATA : S_PTR;
                                end else begin
                                    ack_r  <= 1'b0;
                                    nstate <= S_IDLE;
                                end
                            end else if (state == S_PTR) begin
                                ack_r  <= 1'b1;
                                ptr    <= rbyte;
                                nstate <= S_WDATA;
                            end else begin
                                ack_r  <= 1'b1;
                                nstate <= S_WDATA;
                                ptr    <= ptr + 8'd1;
                                if (ptr[7:2] == 6'd0) begin
                                    case (ptr[1:0])
                                        2'd0: reg0_o <= rbyte;
                                        2'd1: reg1_o <= rbyte;
                                        2'd2: reg2_o <= rbyte;
                                        default: reg3_o <= rbyte;
                                    endcase
                                end
                            end
                        end else if (cnt == 4'd8) begin
                            cnt <= 4'd9;
                        end
                    end
                    S_RDATA: begin
                        if (cnt < 4'd7) begin
                            cnt <= cnt + 4'd1;
                        end else if (cnt == 4'd7) begin
                            ptr <= ptr + 8'd1;
                            cnt <= 4'd8;
                        end else if (cnt == 4'd8) begin
                            cnt <= 4'd9;
                            if (sda_f) state <= S_IDLE;
                        end
                    end
                    default: begin
                    end
                endcase
            end else if (fall_e) begin
                case (state)
                    S_ADDR, S_PTR, S_WDATA: begin
                        if (cnt == 4'd8) begin
                            sda_o <= ~ack_r;
                        end else if (cnt == 4'd9) begin
                            state <= nstate;
                            cnt   <= 4'd0;
                            if (nstate == S_RDATA) begin
                                txb   <= rd_data;
                                sda_o <= rd_data[7];
                            end else begin
                                sda_o <= 1'b1;
                            end
                        end
                    end
                    S_RDATA: begin
                        if (cnt >= 4'd1 && cnt <= 4'd7) begin
                            sda_o <= txb[7 - cnt[2:0]];
                        end else if (cnt == 4'd8) begin
                            sda_o <= 1'b1;
                        end else if (cnt == 4'd9) begin
                            txb   <= rd_data;
                            sda_o <= rd_data[7];
                            cnt   <= 4'd0;
                        end
                    end
                    default: begin
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
