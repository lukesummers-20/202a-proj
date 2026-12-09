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

    typedef enum logic [2:0] {IDLE, RX, ACKW, ACKP, TX, MACK, MACKOK} st_t;
    st_t state;

    // synchronizers + glitch filters
    logic scl_s1, scl_s2, sda_s1, sda_s2;
    logic scl_f, sda_f, scl_p, sda_p;
    logic [2:0] scl_c, sda_c;

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= scl;
            scl_s2 <= scl;
            sda_s1 <= sda_i;
            sda_s2 <= sda_i;
            scl_f  <= scl;
            sda_f  <= sda_i;
            scl_p  <= scl;
            sda_p  <= sda_i;
            scl_c  <= 3'd0;
            sda_c  <= 3'd0;
        end else begin
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;
            scl_p  <= scl_f;
            sda_p  <= sda_f;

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
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    always_comb begin
        scl_rise = scl_f & ~scl_p;
        scl_fall = ~scl_f & scl_p;
        start_c  = scl_f & scl_p & sda_p & ~sda_f;
        stop_c   = scl_f & scl_p & ~sda_p & sda_f;
    end

    logic [7:0] ptr;
    logic [7:0] sh;
    logic [7:0] tx_sh;
    logic [3:0] cnt;
    logic       is_addr, first, rw;

    logic [7:0] rdata;
    always_comb begin
        case (ptr)
            8'd0:    rdata = reg0_o;
            8'd1:    rdata = reg1_o;
            8'd2:    rdata = reg2_o;
            8'd3:    rdata = reg3_o;
            8'd4:    rdata = reg4_i;
            8'd5:    rdata = reg5_i;
            8'd6:    rdata = reg6_i;
            8'd7:    rdata = reg7_i;
            default: rdata = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            state   <= IDLE;
            sda_o   <= 1'b1;
            reg0_o  <= 8'h00;
            reg1_o  <= 8'h00;
            reg2_o  <= 8'h00;
            reg3_o  <= 8'h00;
            ptr     <= 8'h00;
            sh      <= 8'h00;
            tx_sh   <= 8'h00;
            cnt     <= 4'd0;
            is_addr <= 1'b0;
            first   <= 1'b0;
            rw      <= 1'b0;
        end else begin
            if (start_c) begin
                state   <= RX;
                cnt     <= 4'd0;
                is_addr <= 1'b1;
                first   <= 1'b1;
                sda_o   <= 1'b1;
            end else if (stop_c) begin
                state <= IDLE;
                sda_o <= 1'b1;
            end else begin
                case (state)
                    IDLE: begin
                        sda_o <= 1'b1;
                    end
                    RX: begin
                        if (scl_rise) begin
                            sh <= {sh[6:0], sda_f};
                            if (cnt == 4'd7) begin
                                state <= ACKW;
                                cnt   <= 4'd0;
                            end else begin
                                cnt <= cnt + 4'd1;
                            end
                        end
                    end
                    ACKW: begin
                        if (scl_fall) begin
                            if (is_addr) begin
                                is_addr <= 1'b0;
                                if (sh[7:1] == 7'h3C) begin
                                    sda_o <= 1'b0;
                                    rw    <= sh[0];
                                    state <= ACKP;
                                end else begin
                                    sda_o <= 1'b1;
                                    state <= IDLE;
                                end
                            end else begin
                                sda_o <= 1'b0;
                                state <= ACKP;
                                if (first) begin
                                    first <= 1'b0;
                                    ptr   <= sh;
                                end else begin
                                    ptr <= ptr + 8'd1;
                                    case (ptr)
                                        8'd0:    reg0_o <= sh;
                                        8'd1:    reg1_o <= sh;
                                        8'd2:    reg2_o <= sh;
                                        8'd3:    reg3_o <= sh;
                                        default: ;
                                    endcase
                                end
                            end
                        end
                    end
                    ACKP: begin
                        if (scl_fall) begin
                            if (rw) begin
                                sda_o <= rdata[7];
                                tx_sh <= {rdata[6:0], 1'b0};
                                cnt   <= 4'd1;
                                ptr   <= ptr + 8'd1;
                                state <= TX;
                            end else begin
                                sda_o <= 1'b1;
                                cnt   <= 4'd0;
                                state <= RX;
                            end
                        end
                    end
                    TX: begin
                        if (scl_fall) begin
                            if (cnt == 4'd8) begin
                                sda_o <= 1'b1;
                                state <= MACK;
                            end else begin
                                sda_o <= tx_sh[7];
                                tx_sh <= {tx_sh[6:0], 1'b0};
                                cnt   <= cnt + 4'd1;
                            end
                        end
                    end
                    MACK: begin
                        if (scl_rise) begin
                            if (sda_f) state <= IDLE;
                            else       state <= MACKOK;
                        end
                    end
                    MACKOK: begin
                        if (scl_fall) begin
                            sda_o <= rdata[7];
                            tx_sh <= {rdata[6:0], 1'b0};
                            cnt   <= 4'd1;
                            ptr   <= ptr + 8'd1;
                            state <= TX;
                        end
                    end
                    default: begin
                        state <= IDLE;
                        sda_o <= 1'b1;
                    end
                endcase
            end
        end
    end

endmodule
